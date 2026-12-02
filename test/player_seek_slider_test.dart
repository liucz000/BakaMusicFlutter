import 'dart:ui' as ui;

import 'package:baka_music/player/player_seek_glow.dart';
import 'package:baka_music/player/player_seek_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> showSlider(
  WidgetTester tester, {
  double value = .2,
  ValueChanged<double>? onChanged,
  ValueChanged<double>? onChangeEnd,
  VoidCallback? onChangeCancel,
  TextDirection direction = TextDirection.ltr,
  bool reducedMotion = false,
  Widget Function(Widget)? wrap,
}) async {
  final slider = SizedBox(
    width: 240,
    child: PlayerSeekSlider(
      value: value,
      color: Colors.cyan,
      onChanged: onChanged,
      onChangeEnd: onChangeEnd,
      onChangeCancel: onChangeCancel,
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reducedMotion),
        child: Directionality(
          textDirection: direction,
          child: Scaffold(body: Center(child: wrap?.call(slider) ?? slider)),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('real glow shader paints textured head and mirrors at DPR 1 and 3', (
    tester,
  ) async {
    for (final ratio in [1.0, 3.0]) {
      final program = await tester.runAsync(
        () => ui.FragmentProgram.fromAsset('shaders/player_seek_glow.frag'),
      );
      expect(program, isNotNull);
      program!.fragmentShader().dispose();
      // Decode the actual texture under real async execution too. Merely
      // settling frames can leave the production loader in its fallback state.
      await tester.runAsync(() async {
        final bytes = await rootBundle.load('assets/player/seek_glow_head.png');
        final codec = await ui.instantiateImageCodec(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
        try {
          final frame = await codec.getNextFrame();
          expect(frame.image.width, greaterThan(0));
          frame.image.dispose();
        } finally {
          codec.dispose();
        }
      });
      final key = GlobalKey();
      Future<void> mount(TextDirection direction, double value) =>
          tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(devicePixelRatio: ratio),
              child: Directionality(
                textDirection: direction,
                child: Center(
                  child: RepaintBoundary(
                    key: key,
                    child: SizedBox(
                      width: 320,
                      height: 36,
                      child: PlayerSeekGlow(
                        value: value,
                        trackHeight: 4.5,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
      Future<Uint8List> pixels() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        return (await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: ratio);
          try {
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            return Uint8List.fromList(
              data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            );
          } finally {
            image.dispose();
          }
        }))!;
      }

      final width = (320 * ratio).round();
      final height = (36 * ratio).round();
      int headPixels(Uint8List rgba) {
        var count = 0;
        for (var y = 0; y < height; y++) {
          if (((y + .5) / ratio - 18).abs() <= 2.25 + 1 / ratio) continue;
          for (var x = 0; x < width; x++) {
            if (rgba[(y * width + x) * 4 + 3] > 2) count++;
          }
        }
        return count;
      }

      await mount(TextDirection.ltr, .5);
      var ltr = await pixels();
      // The loader owns an independent shader/image future. Give those native
      // callbacks real event-loop turns, pumping their resulting state updates.
      for (var attempt = 0; attempt < 20 && headPixels(ltr) == 0; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        ltr = await pixels();
      }
      expect(
        headPixels(ltr),
        greaterThan(0),
        reason: 'A plain rounded-track fallback has no textured head outside the track.',
      );
      await mount(TextDirection.rtl, .5);
      await tester.pump();
      final rtl = await pixels();
      expect(headPixels(rtl), greaterThan(0));
      var alphaError = 0;
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          alphaError +=
              (ltr[(y * width + x) * 4 + 3] -
                      rtl[(y * width + width - x - 1) * 4 + 3])
                  .abs();
        }
      }
      expect(
        alphaError / (width * height),
        lessThan(1),
        reason:
            'RTL must mirror the complete shader, including its textured head.',
      );
      for (final value in [0.0, 1.0]) {
        await mount(TextDirection.ltr, value);
        await tester.pump();
        final endpoint = await pixels();
        expect(endpoint.any((byte) => byte != 0), isTrue);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });
  for (final direction in TextDirection.values) {
    testWidgets('full-width taps commit only on release in $direction', (
      tester,
    ) async {
      final changes = <double>[];
      final ends = <double>[];
      await showSlider(
        tester,
        onChanged: changes.add,
        onChangeEnd: ends.add,
        direction: direction,
      );
      final rect = tester.getRect(find.byType(PlayerSeekSlider));
      expect(rect.size, const Size(240, 36));
      expect(find.byType(Slider), findsNothing);
      for (final fraction in [0.0, .5, 1.0]) {
        final x = fraction == 1
            ? rect.right - .001
            : rect.left + rect.width * fraction;
        final gesture = await tester.startGesture(Offset(x, rect.center.dy));
        await tester.pump();
        final priorEnds = ends.length;
        expect(
          priorEnds,
          fraction == 0
              ? 0
              : fraction == .5
              ? 1
              : 2,
        );
        await gesture.up();
        await tester.pump();
        final expected = direction == TextDirection.ltr
            ? fraction
            : 1 - fraction;
        expect(ends.last, closeTo(expected, .00001));
        expect(changes.last, closeTo(expected, .00001));
      }
    });
  }

  testWidgets('press springs between resting and expanded track geometry', (
    tester,
  ) async {
    await showSlider(tester, onChanged: (_) {}, onChangeEnd: (_) {});
    double height() =>
        tester.widget<PlayerSeekGlow>(find.byType(PlayerSeekGlow)).trackHeight;
    expect(height(), 4.5);
    expect(
      tester.widget<PlayerSeekGlow>(find.byType(PlayerSeekGlow)).color,
      Colors.cyan,
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PlayerSeekSlider)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(height(), greaterThan(4.5));
    expect(height(), lessThan(9.5));
    await tester.pumpAndSettle();
    expect(height(), closeTo(9.5, .01));
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(height(), lessThan(9.5));
    expect(height(), greaterThan(4.5));
    await tester.pumpAndSettle();
    expect(height(), closeTo(4.5, .01));
  });

  testWidgets('reduced motion snaps press and cancelled release geometry', (
    tester,
  ) async {
    final ends = <double>[];
    var cancellations = 0;
    await showSlider(
      tester,
      reducedMotion: true,
      onChanged: (_) {},
      onChangeEnd: ends.add,
      onChangeCancel: () => cancellations++,
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PlayerSeekSlider)),
    );
    await tester.pump();
    expect(
      tester.widget<PlayerSeekGlow>(find.byType(PlayerSeekGlow)).trackHeight,
      9.5,
    );
    await gesture.cancel();
    await tester.pump();
    expect(
      tester.widget<PlayerSeekGlow>(find.byType(PlayerSeekGlow)).trackHeight,
      4.5,
    );
    expect(ends, isEmpty);
    expect(cancellations, 1);
  });

  testWidgets('horizontal drag owns seeking and clamps outside both ends', (
    tester,
  ) async {
    final changes = <double>[];
    final ends = <double>[];
    var parentDrags = 0;
    await showSlider(
      tester,
      onChanged: changes.add,
      onChangeEnd: ends.add,
      wrap: (child) => GestureDetector(
        onHorizontalDragUpdate: (_) => parentDrags++,
        child: child,
      ),
    );
    final rect = tester.getRect(find.byType(PlayerSeekSlider));
    final gesture = await tester.startGesture(rect.center);
    await gesture.moveTo(Offset(rect.right + 30, rect.center.dy));
    await tester.pump();
    expect(changes.last, 1);
    expect(ends, isEmpty);
    await gesture.moveTo(Offset(rect.left - 30, rect.center.dy));
    await tester.pump();
    expect(changes.last, 0);
    await gesture.up();
    await tester.pump();
    expect(ends, [0]);
    expect(parentDrags, 0);
  });

  testWidgets('vertical parent gesture cancels preview without seeking', (
    tester,
  ) async {
    final ends = <double>[];
    var verticalUpdates = 0;
    var cancellations = 0;
    await showSlider(
      tester,
      onChanged: (_) {},
      onChangeEnd: ends.add,
      onChangeCancel: () => cancellations++,
      wrap: (child) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (_) => verticalUpdates++,
        child: SizedBox(height: 300, child: Center(child: child)),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PlayerSeekSlider)),
    );
    await gesture.moveBy(const Offset(0, 40));
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(verticalUpdates, greaterThan(0));
    expect(ends, isEmpty);
    expect(cancellations, 1);
  });

  testWidgets('a second pointer cancels the pending seek', (tester) async {
    final ends = <double>[];
    var cancellations = 0;
    await showSlider(
      tester,
      onChanged: (_) {},
      onChangeEnd: ends.add,
      onChangeCancel: () => cancellations++,
    );
    final rect = tester.getRect(find.byType(PlayerSeekSlider));
    final first = await tester.startGesture(rect.center, pointer: 1);
    await first.moveBy(const Offset(40, 0));
    await tester.pump();
    final second = await tester.startGesture(rect.center, pointer: 2);
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pump();
    expect(ends, isEmpty);
    expect(cancellations, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard and semantic adjustments remain accessible', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final changes = <double>[];
      final ends = <double>[];
      await showSlider(tester, onChanged: changes.add, onChangeEnd: ends.add);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(ends.last, greaterThan(.2));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(ends.last, lessThanOrEqualTo(.2));
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      expect(ends.last, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      expect(ends.last, 1);
      final node = tester.getSemantics(find.byType(PlayerSeekSlider));
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.increase),
        isTrue,
      );
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.decrease),
        isTrue,
      );
      node.owner!.performAction(node.id, SemanticsAction.decrease);
      await tester.pump();
      expect(changes.last, lessThan(1));
      expect(ends.last, changes.last);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('disabled seek ignores pointers and accessibility adjustment', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final ends = <double>[];
      await showSlider(tester, onChangeEnd: ends.add);
      final slider = find.byType(PlayerSeekSlider);
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await gesture.moveBy(const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(
        tester.widget<PlayerSeekGlow>(find.byType(PlayerSeekGlow)).trackHeight,
        4.5,
      );
      await gesture.up();
      await tester.pump();
      expect(ends, isEmpty);
      final data = tester.getSemantics(slider).getSemanticsData();
      expect(data.hasAction(SemanticsAction.increase), isFalse);
      expect(data.hasAction(SemanticsAction.decrease), isFalse);
    } finally {
      semantics.dispose();
    }
  });
}
