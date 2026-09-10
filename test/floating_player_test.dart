import 'package:baka_music/widgets/floating_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('restores saved position and clamps it to the viewport', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'player.floating.position.v1': ['0.25', '2.0'],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            height: 700,
            child: DraggablePlayerAnchor(
              label: 'Track',
              onTap: () {},
              child: const ColoredBox(
                key: Key('saved-ball'),
                color: Colors.red,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(const Key('saved-ball'))),
      const Offset(92, 520),
    );
  });
  testWidgets('drag stays in bounds, preserves position and does not tap', (
    tester,
  ) async {
    var taps = 0;
    var backgroundTaps = 0;
    const ball = Key('ball');
    Widget host({
      double width = 400,
      double height = 700,
      bool visible = true,
    }) => MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  onTap: () => backgroundTaps++,
                  child: const ColoredBox(color: Colors.white),
                ),
              ),
              if (visible)
                Positioned.fill(
                  child: DraggablePlayerAnchor(
                    onTap: () => taps++,
                    label: 'Track',
                    child: const ColoredBox(key: ball, color: Colors.red),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(30, 30));
    expect(backgroundTaps, 1);
    await tester.tap(find.byKey(ball));
    expect(taps, 1);
    await tester.drag(find.byKey(ball), const Offset(-120, -160));
    await tester.pump();
    expect(taps, 1);
    final dragged = tester.getTopLeft(find.byKey(ball));
    final preferences = await SharedPreferences.getInstance();
    final saved = preferences.getStringList('player.floating.position.v1')!;
    expect(double.parse(saved[0]), closeTo((dragged.dx - 16) / 304, .0001));
    expect(double.parse(saved[1]), closeTo((dragged.dy - 16) / 504, .0001));
    await tester.pumpWidget(host(visible: false));
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(ball)), dragged);

    await tester.pumpWidget(host(width: 240, height: 300));
    var rect = tester.getRect(find.byKey(ball));
    expect(rect.right, lessThanOrEqualTo(224));
    expect(rect.bottom, lessThanOrEqualTo(284));
    await tester.drag(find.byKey(ball), const Offset(-1000, -1000));
    await tester.pump();
    rect = tester.getRect(find.byKey(ball));
    expect(rect.left, 16);
    expect(rect.top, 16);
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });
}
