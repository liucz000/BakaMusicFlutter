import 'dart:ui' as ui;

import 'package:baka_music/player/scrolling_song_title.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _CountingScaler extends TextScaler {
  final List<int> _calls = [0];
  int get calls => _calls.single;
  set calls(int value) => _calls[0] = value;

  @override
  double scale(double fontSize) {
    calls++;
    return fontSize;
  }

  @override
  double get textScaleFactor => 1;
}

void main() {
  const longTitle = '很长的歌曲名称 / A very long song title with featured artists';
  final captureKey = GlobalKey();

  testWidgets('unchanged parent rebuilds reuse title measurement', (
    tester,
  ) async {
    final scaler = _CountingScaler();
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: scaler),
          child: Center(
            child: SizedBox(
              width: 180,
              child: StatefulBuilder(
                builder: (context, setState) {
                  rebuild = setState;
                  return ScrollingSongTitle(
                    'Short',
                    style: const TextStyle(fontSize: 24),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    scaler.calls = 0;
    for (var i = 0; i < 20; i++) {
      rebuild(() {});
      await tester.pump();
    }
    debugPrint(
      'scrolling title: ${scaler.calls} scale calls for 20 unchanged builds',
    );
    expect(scaler.calls, lessThanOrEqualTo(40));
    scaler.calls = 0;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/system',
      const JSONMessageCodec().encodeMessage({'type': 'fontsChange'}),
      (_) {},
    );
    await tester.pump();
    expect(
      scaler.calls,
      greaterThan(2),
      reason: 'System font changes must remeasure',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/system',
      const JSONMessageCodec().encodeMessage({'type': 'fontsChange'}),
      (_) {},
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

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
                child: RepaintBoundary(
                  key: captureKey,
                  child: ScrollingSongTitle(
                    title,
                    style: const TextStyle(fontSize: 24, height: 1.2),
                  ),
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

  Future<List<int>> pixels(
    WidgetTester tester,
  ) async => (await tester.runAsync(() async {
    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return bytes!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }))!;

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

  testWidgets('long titles ease into a constant-speed seamless loop', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await mount(tester);
    final text = tester.widget<Text>(find.text(longTitle).first);
    expect(text.maxLines, 1);
    expect(text.softWrap, isFalse);
    expect(find.bySemanticsLabel(longTitle), findsOneWidget);
    expect(find.text(longTitle), findsNWidgets(2));
    final width = tester.getSize(find.text(longTitle).first).width;
    final stride = width + 48;
    expect(offset(tester), 0);
    await tester.pump(const Duration(milliseconds: 800));
    expect(offset(tester), 0);
    await tester.pump(const Duration(milliseconds: 250));
    expect(offset(tester), closeTo(-1.5, 0.01));
    await tester.pump(const Duration(milliseconds: 250));
    expect(offset(tester), closeTo(-8, 0.01));
    await tester.pump(const Duration(seconds: 1));
    expect(offset(tester), closeTo(-40, 0.01));
    await tester.pump(const Duration(seconds: 1));
    expect(offset(tester), closeTo(-72, 0.01));
    final remaining = (stride - 72) / 32;
    await tester.pump(
      Duration(microseconds: (remaining * 1000000).ceil() - 1000),
    );
    final incomingBefore = tester.getTopLeft(find.text(longTitle).last).dx;
    expect(offset(tester), closeTo(-stride, 0.05));
    await tester.pump(const Duration(milliseconds: 2));
    final incomingAfter = tester.getTopLeft(find.text(longTitle).first).dx;
    expect(incomingBefore - incomingAfter, closeTo(0.064, 0.01));
    expect(offset(tester), closeTo(0, 0.05));
    await tester.pump(const Duration(seconds: 1));
    expect(offset(tester), closeTo(-32, 0.05));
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

  for (final direction in TextDirection.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'seam keeps direction, speed and fading $direction scale=$scale',
        (tester) async {
          final semantics = tester.ensureSemantics();
          await mount(tester, direction: direction, scale: scale);
          final stride =
              tester.getSize(find.text(longTitle).first).width + 48 * scale;
          final sign = direction == TextDirection.ltr ? -1 : 1;
          await tester.pump(const Duration(seconds: 2));
          final firstOffset = offset(tester);
          expect(firstOffset, closeTo(sign * 30.4 * scale, 0.01));
          final mask = tester.widget<ShaderMask>(find.byType(ShaderMask));
          expect(mask.blendMode, BlendMode.dstIn);
          final cache = tester.widget<RepaintBoundary>(
            find.descendant(
              of: find.byType(ScrollingSongTitle),
              matching: find.byType(RepaintBoundary),
            ),
          );
          expect(cache.child, isA<Row>());
          await tester.pump(
            Duration(microseconds: (stride / (32 * scale) * 1000000).round()),
          );
          expect(offset(tester), closeTo(firstOffset, 0.01));
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            offset(tester) - firstOffset,
            closeTo(sign * 3.2 * scale, 0.01),
          );
          expect(find.bySemanticsLabel(longTitle), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          semantics.dispose();
        },
      );
    }
  }

  testWidgets('nearly fitting titles have a fixed readable speed', (
    tester,
  ) async {
    await mount(tester);
    final width = tester.getSize(find.text(longTitle).first).width;
    await mount(tester, width: width - 1);
    await tester.pump(const Duration(seconds: 2));
    expect(offset(tester), closeTo(-30.4, 0.01));
    await tester.pump(const Duration(seconds: 1));
    expect(offset(tester), closeTo(-62.4, 0.01));
    await tester.pumpWidget(const SizedBox());
  });

  for (final direction in TextDirection.values) {
    testWidgets(
      'painted loop repeats without blank frames or fading flashes $direction',
      (tester) async {
        await mount(tester, direction: direction);
        final stride = tester.getSize(find.text(longTitle).first).width + 48;
        await tester.pump(const Duration(seconds: 2));
        final before = await pixels(tester);
        expect(
          [for (int index = 3; index < before.length; index += 4) before[index]]
              .where((alpha) => alpha > 0)
              .length,
          greaterThan(100),
        );
        await tester.pump(
          Duration(microseconds: (stride / 32 * 1000000).round()),
        );
        final after = await pixels(tester);
        expect(after.length, before.length);
        final difference = [
          for (int index = 0; index < before.length; index++)
            (after[index] - before[index]).abs(),
        ].fold<int>(0, (sum, value) => sum + value);
        expect(difference / before.length, lessThan(0.01));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('zero-width and unbounded layouts never start a ticker', (
    tester,
  ) async {
    await mount(tester, width: 0);
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pumpWidget(
      const MaterialApp(
        home: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ScrollingSongTitle(longTitle, style: TextStyle(fontSize: 24)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.takeException(), isNull);
  });
}
