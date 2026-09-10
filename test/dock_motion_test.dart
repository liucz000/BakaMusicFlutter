import 'dart:ui' as ui;

import 'package:baka_music/widgets/glass_dock.dart';
import 'package:baka_music/ui/shell/retained_tab_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget app(Widget child) => MiuixSystemTheme(
    child: MaterialApp(
      home: Scaffold(body: Center(child: child)),
    ),
  );
  testWidgets('press grows capsule, drag previews, release commits once', (
    tester,
  ) async {
    int selected = 0, calls = 0;
    await tester.pumpWidget(
      app(
        SizedBox(
          width: 328,
          child: StatefulBuilder(
            builder: (context, setState) => GlassNavigationBar(
              index: selected,
              onSelected: (i) {
                calls++;
                setState(() => selected = i);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(GlassNavigationBar));
    final gesture = await tester.startGesture(
      Offset(rect.left + 44, rect.center.dy),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    Transform transform() => tester.widget<Transform>(
      find.byKey(const ValueKey('dock-indicator-transform')),
    );
    expect(transform().transform.storage[0], greaterThan(1.15));
    await gesture.moveBy(const Offset(225, 0));
    await tester.pump();
    final indicator = tester.widget<Positioned>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('dock-indicator-transform')),
            matching: find.byType(Positioned),
          )
          .first,
    );
    expect(
      indicator.left,
      closeTo(229, .01),
      reason: 'No spring catch-up during direct dragging',
    );
    expect(selected, 0);
    expect(calls, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(selected, 3);
    expect(calls, 1);
    expect(transform().transform.storage[0], closeTo(1, .002));
    expect(tester.takeException(), isNull);
  });
  testWidgets('cancel drag restores selected tab without navigation', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      app(
        SizedBox(
          width: 328,
          child: GlassNavigationBar(index: 1, onSelected: (_) => calls++),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(GlassNavigationBar));
    final gesture = await tester.startGesture(
      Offset(rect.left + 124, rect.center.dy),
    );
    await gesture.moveBy(const Offset(160, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'complete pages slide; state survives; interruption settles correctly',
    (tester) async {
      var index = 0;
      late StateSetter update;
      final controllers = List.generate(4, (_) => TextEditingController());
      addTearDown(() {
        for (final c in controllers) {
          c.dispose();
        }
      });
      await tester.pumpWidget(
        app(
          SizedBox(
            width: 360,
            height: 600,
            child: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return RetainedTabView(
                  index: index,
                  children: [
                    for (var i = 0; i < 4; i++)
                      ColoredBox(
                        key: ValueKey('page$i'),
                        color: Colors.white,
                        child: Column(
                          children: [
                            Text('Header $i'),
                            TextField(controller: controllers[i]),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      controllers[0].text = 'retained query';
      update(() => index = 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      final incoming = tester
          .getTopLeft(find.byKey(const ValueKey('page1')))
          .dx;
      final origin = tester.getTopLeft(find.byType(RetainedTabView)).dx;
      expect(incoming, greaterThan(origin));
      expect(incoming, lessThan(origin + 360));
      update(() => index = 3);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      update(() => index = 0);
      await tester.pumpAndSettle();
      expect(find.text('Header 0'), findsOneWidget);
      expect(find.text('retained query'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('live backdrop updates when only content behind it changes', (
    tester,
  ) async {
    final color = ValueNotifier(Colors.red);
    addTearDown(color.dispose);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      app(
        RepaintBoundary(
          key: boundary,
          child: SizedBox(
            width: 200,
            height: 64,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ValueListenableBuilder(
                  valueListenable: color,
                  builder: (_, value, _) => ColoredBox(color: value),
                ),
                const GlassDockSurface(child: SizedBox.expand()),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<List<int>> pixel() async => (await tester.runAsync(() async {
      final image =
          await (boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage();
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final offset = (32 * image.width + 100) * 4;
      final result = [bytes.getUint8(offset), bytes.getUint8(offset + 2)];
      image.dispose();
      return result;
    }))!;
    final red = await pixel();
    color.value = Colors.blue;
    await tester.pump();
    final blue = await pixel();
    expect(red[0], greaterThan(blue[0]));
    expect(blue[1], greaterThan(red[1]));
  });
}
