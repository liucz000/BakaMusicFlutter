import 'dart:ui' show ImageByteFormat;

import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _captureKey = ValueKey('route-frame');
const _originKey = ValueKey('origin');

Future<List<int>> _frameReds(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_captureKey),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      final reds = <int>[];
      for (final x in [
        4,
        image.width ~/ 4,
        image.width ~/ 2,
        image.width - 5,
      ]) {
        final offset = ((image.height ~/ 2) * image.width + x) * 4;
        expect(bytes.getUint8(offset + 3), 255);
        reds.add(bytes.getUint8(offset));
      }
      return reds;
    } finally {
      image.dispose();
    }
  }))!;
}

Future<void> _frames(WidgetTester tester, String phase) async {
  for (var frame = 0; frame < 36; frame++) {
    expect(
      await _frameReds(tester),
      everyElement(inInclusiveRange(20, 65)),
      reason: '$phase frame $frame must contain actual page content',
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('back gesture cancel and commit $platform', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        RepaintBoundary(
          key: _captureKey,
          child: MaterialApp(
            navigatorKey: navigator,
            theme: ThemeData(
              platform: platform,
              pageTransitionsTheme: appPageTransitionsTheme,
            ),
            home: const ColoredBox(color: Color(0xff203050)),
          ),
        ),
      );
      final route = AdaptivePageRoute<void>(
        builder: (_) =>
            const ColoredBox(key: ValueKey('detail'), color: Color(0xff304020)),
      );
      navigator.currentState!.push(route);
      await tester.pumpAndSettle();
      final detail = tester.element(find.byKey(const ValueKey('detail')));
      Future<void> backEvent(String method, [double progress = 0]) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, {
              'touchOffset': [5.0 + progress * 300, 422.0],
              'progress': progress,
              'swipeEdge': 0,
            }),
          ),
          (_) {},
        );
      }

      for (final commit in [false, true]) {
        TestGesture? gesture;
        if (platform == TargetPlatform.android) {
          await backEvent('startBackGesture');
          await backEvent('updateBackGestureProgress', commit ? 0.8 : 0.25);
        } else {
          gesture = await tester.startGesture(const Offset(1, 422));
          await gesture.moveBy(Offset(commit ? 300 : 100, 0));
        }
        await tester.pump(const Duration(milliseconds: 200));
        expect(navigator.currentState!.userGestureInProgress, isTrue);
        expect(
          await _frameReds(tester),
          everyElement(inInclusiveRange(20, 65)),
        );
        if (platform == TargetPlatform.android) {
          await backEvent(commit ? 'commitBackGesture' : 'cancelBackGesture');
        } else {
          await gesture!.up();
        }
        await _frames(tester, 'gesture commit=$commit');
        await tester.pumpAndSettle();
        expect(navigator.currentState!.canPop(), !commit);
        if (!commit) {
          expect(
            tester.element(find.byKey(const ValueKey('detail'))),
            same(detail),
          );
        }
      }
      expect(tester.takeException(), isNull);
    });
  }
  for (final platform in TargetPlatform.values) {
    for (final brightness in Brightness.values) {
      testWidgets('retains route underlay $platform $brightness', (
        tester,
      ) async {
        tester.view.physicalSize = brightness == Brightness.dark
            ? const Size(844, 390)
            : const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          RepaintBoundary(
            key: _captureKey,
            child: MaterialApp(
              navigatorKey: navigator,
              theme: ThemeData(
                platform: platform,
                brightness: brightness,
                pageTransitionsTheme: appPageTransitionsTheme,
                colorScheme: ColorScheme.fromSeed(
                  seedColor: Colors.pink,
                  brightness: brightness,
                ).copyWith(surface: const Color(0xffff00ff)),
              ),
              home: const ColoredBox(key: _originKey, color: Color(0xff203050)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final origin = tester.element(find.byKey(_originKey));
        for (var depth = 1; depth <= 2; depth++) {
          navigator.currentState!.push(
            AdaptivePageRoute<int>(
              builder: (_) => ColoredBox(
                color: Color(depth == 1 ? 0xff304020 : 0xff405030),
              ),
            ),
          );
          await tester.pump();
          await _frames(tester, 'push $depth');
          await tester.pumpAndSettle();
        }
        for (var depth = 2; depth >= 1; depth--) {
          navigator.currentState!.pop(depth);
          await tester.pump();
          await _frames(tester, 'pop $depth');
          await tester.pumpAndSettle();
        }
        expect(tester.element(find.byKey(_originKey)), same(origin));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
