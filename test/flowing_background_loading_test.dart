import 'package:baka_music/player/flowing_background.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'offstage and background app freeze motion without losing phase',
    (tester) async {
      Future<void> show(bool enabled) => tester.pumpWidget(
        MaterialApp(
          home: TickerMode(
            enabled: enabled,
            child: const FlowingBackground(artworkUrl: null),
          ),
        ),
      );
      List<double> phase() => tester
          .widgetList<Transform>(
            find.descendant(
              of: find.byType(FlowingBackground),
              matching: find.byType(Transform),
            ),
          )
          .expand((widget) => widget.transform.storage)
          .toList();
      await show(true);
      await tester.pump(const Duration(seconds: 2));
      final initial = phase();
      await show(false);
      await tester.pump(const Duration(seconds: 10));
      expect(phase(), initial);
      expect(tester.binding.transientCallbackCount, 0);
      await show(true);
      expect(phase(), initial);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 10));
      expect(phase(), initial);
      expect(tester.binding.transientCallbackCount, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(phase(), isNot(equals(initial)));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pause retains background phase and stops scheduling frames', (
    tester,
  ) async {
    Future<void> show(bool playing, {bool reduced = false}) =>
        tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: FlowingBackground(artworkUrl: null, isPlaying: playing),
            ),
          ),
        );
    List<double> phase() => tester
        .widgetList<Transform>(
          find.descendant(
            of: find.byType(FlowingBackground),
            matching: find.byType(Transform),
          ),
        )
        .expand((widget) => widget.transform.storage)
        .toList();
    await show(false);
    expect(tester.binding.transientCallbackCount, 0);
    await show(true);
    await tester.pump(const Duration(seconds: 2));
    final moving = phase();
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await show(false);
    expect(phase(), moving);
    await tester.pump(const Duration(seconds: 10));
    expect(phase(), moving);
    expect(tester.binding.transientCallbackCount, 0);
    await show(true);
    expect(phase(), moving);
    await tester.pump(const Duration(milliseconds: 100));
    expect(phase(), isNot(equals(moving)));
    await show(true, reduced: true);
    final reduced = phase();
    await tester.pump(const Duration(seconds: 3));
    expect(phase(), reduced);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('cold player uses a full-size gradient rather than gray', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: FlowingBackground(artworkUrl: null)),
      ),
    );
    final gradient = find.byWidgetPredicate(
      (widget) =>
          widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).gradient is LinearGradient,
    );
    expect(gradient, findsOneWidget);
    expect(tester.getSize(gradient).width, greaterThan(0));
    expect(tester.getSize(gradient).height, greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
