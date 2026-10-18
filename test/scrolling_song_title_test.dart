import 'package:baka_music/player/scrolling_song_title.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const longTitle = '很长的歌曲名称 / A very long song title with featured artists';

  Future<void> mount(
    WidgetTester tester, {
    String title = longTitle,
    double width = 180,
    double scale = 1,
    bool reducedMotion = false,
    TextDirection direction = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            textScaler: TextScaler.linear(scale),
            disableAnimations: reducedMotion,
          ),
          child: Directionality(
            textDirection: direction,
            child: Center(
              child: SizedBox(
                width: width,
                child: ScrollingSongTitle(
                  title,
                  style: const TextStyle(fontSize: 24, height: 1.2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  double offset(WidgetTester tester) => tester
      .widget<Transform>(
        find.descendant(
          of: find.byType(ScrollingSongTitle),
          matching: find.byType(Transform),
        ),
      )
      .transform
      .storage[12];

  testWidgets('short titles stay still on one line', (tester) async {
    await mount(tester, title: 'Short');
    final text = tester.widget<Text>(find.text('Short'));
    expect(text.maxLines, 1);
    expect(text.softWrap, isFalse);
    expect(
      find.descendant(
        of: find.byType(ScrollingSongTitle),
        matching: find.byType(AnimatedBuilder),
      ),
      findsNothing,
    );
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('long titles pause, scroll to the end, pause and return', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await mount(tester);
    final text = tester.widget<Text>(find.text(longTitle));
    expect(text.maxLines, 1);
    expect(text.softWrap, isFalse);
    expect(find.bySemanticsLabel(longTitle), findsOneWidget);
    final overflow =
        tester.widget<OverflowBox>(find.byType(OverflowBox)).maxWidth! - 180;
    expect(offset(tester), 0);
    await tester.pump(const Duration(seconds: 1));
    expect(offset(tester), 0);
    await tester.pump(const Duration(seconds: 1));
    expect(offset(tester), closeTo(-14, 0.1));
    final travelMs = (overflow / 28 * 1000).ceil();
    await tester.pump(Duration(milliseconds: travelMs));
    expect(offset(tester), closeTo(-overflow, 0.1));
    await tester.pump(const Duration(milliseconds: 500));
    expect(offset(tester), closeTo(-overflow, 0.1));
    await tester.pump(const Duration(seconds: 1));
    expect(offset(tester), greaterThan(-overflow));
    await tester.pump(Duration(milliseconds: travelMs));
    expect(offset(tester), closeTo(0, 0.1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    expect(tester.hasRunningAnimations, isFalse);
    semantics.dispose();
  });

  testWidgets('track and width changes reset scrolling and stop when fitting', (
    tester,
  ) async {
    await mount(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(offset(tester), lessThan(0));
    await mount(tester, title: '$longTitle (Live)');
    expect(offset(tester), 0);
    await tester.pump(const Duration(seconds: 3));
    expect(offset(tester), lessThan(0));
    await mount(tester, title: '$longTitle (Live)', width: 240);
    expect(offset(tester), 0);
    await mount(tester, title: 'Short');
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    expect(find.byType(OverflowBox), findsNothing);
  });

  testWidgets('large text triggers scrolling only when it overflows', (
    tester,
  ) async {
    await mount(tester, title: 'Song', width: 180);
    expect(find.byType(OverflowBox), findsNothing);
    await mount(tester, title: 'Song', width: 180, scale: 3);
    expect(find.byType(OverflowBox), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(offset(tester), lessThan(0));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion stops scrolling and uses single-line ellipsis', (
    tester,
  ) async {
    await mount(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(offset(tester), lessThan(0));
    await mount(tester, reducedMotion: true);
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    expect(find.byType(OverflowBox), findsNothing);
    expect(
      tester.widget<Text>(find.text(longTitle)).overflow,
      TextOverflow.ellipsis,
    );
    await mount(tester);
    expect(offset(tester), 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('RTL titles scroll from the right without layout overflow', (
    tester,
  ) async {
    await mount(tester, direction: TextDirection.rtl);
    await tester.pump(const Duration(seconds: 3));
    expect(offset(tester), greaterThan(0));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
