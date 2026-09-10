import 'package:baka_music/player/flowing_background.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
