import 'dart:ui' as ui;

import 'package:baka_music/player/player_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/ui/adaptive/adaptive_display.dart';
import 'package:baka_music/ui/appearance.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const slideKey = ValueKey('player-page-slide');
  const surfaceKey = ValueKey('test-player');
  const originColor = Color(0xFF24863A);
  const nativeCorners = BorderRadius.only(
    topLeft: Radius.circular(42),
    topRight: Radius.circular(40),
    bottomRight: Radius.circular(32),
    bottomLeft: Radius.circular(30),
  );
  final captureKey = GlobalKey();
  late GlobalKey<NavigatorState> navigator;

  Future<void> mount(
    WidgetTester tester, {
    Widget? content,
    bool blocked = false,
    Brightness brightness = Brightness.light,
    bool reduceMotion = false,
    bool carDisplay = false,
  }) async {
    navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          navigatorKey: navigator,
          theme: ThemeData(
            brightness: brightness,
            pageTransitionsTheme: appPageTransitionsTheme,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reduceMotion)
                .applyDisplayCornerRadii(nativeCorners),
            child: carDisplay ? AdaptiveDisplay(child: child!) : child!,
          ),
          home: const ColoredBox(color: originColor),
        ),
      ),
    );
    navigator.currentState!.push(
      PlayerPageRoute(
        reduceMotion: reduceMotion,
        builder: (_) => PopScope(
          canPop: !blocked,
          child: ColoredBox(
            key: surfaceKey,
            color: const Color(0xFF162431),
            child: content ?? const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  double offset(WidgetTester tester) =>
      tester.widget<FractionalTranslation>(find.byKey(slideKey)).translation.dy;

  BorderRadiusGeometry corners(WidgetTester tester) => tester
      .widget<ClipRRect>(find.byKey(const ValueKey('player-page-corners')))
      .borderRadius;

  testWidgets('car scaling preserves physical native player corners', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(2560, 1440);
    addTearDown(tester.view.reset);
    AppearanceSettings.instance.value = const AppearanceOptions();
    addTearDown(() {
      AppearanceSettings.instance.value = const AppearanceOptions();
    });
    const channel = MethodChannel('cc.baka.music/screen');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => [42.0, 40.0, 32.0, 30.0],
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    await mount(tester, carDisplay: true);
    await tester.pump(const Duration(milliseconds: 80));
    expect(corners(tester), nativeCorners / 2);
    await tester.pumpAndSettle();
    expect(corners(tester), BorderRadius.zero);
    final gesture = await tester.startGesture(const Offset(1000, 400));
    await gesture.moveBy(const Offset(0, 30));
    await gesture.moveBy(const Offset(0, 180));
    await tester.pump();
    expect(corners(tester), nativeCorners / 2);
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(corners(tester), BorderRadius.zero);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  Future<void> checkCornerPaint(
    WidgetTester tester, {
    Color expectedColor = const Color(0xFF162431),
  }) async {
    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      for (final position in [
        0,
        image.width - 1,
        (image.height - 1) * image.width,
        image.height * image.width - 1,
      ]) {
        final argb = expectedColor.toARGB32();
        expect(bytes.getUint8(position * 4), (argb >> 16) & 0xFF);
        expect(bytes.getUint8(position * 4 + 1), (argb >> 8) & 0xFF);
        expect(bytes.getUint8(position * 4 + 2), argb & 0xFF);
        expect(bytes.getUint8(position * 4 + 3), (argb >> 24) & 0xFF);
      }
      image.dispose();
    });
  }

  Future<void> sendBack(
    WidgetTester tester,
    String method, [
    double progress = 0,
  ]) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/backgesture',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, {
          'touchOffset': [5.0 + progress * 300, 300.0],
          'progress': progress,
          'swipeEdge': 0,
        }),
      ),
      (_) {},
    );
    await tester.pump();
  }

  Future<void> checkOriginPaint(WidgetTester tester) async {
    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final position = (10 * image.width + image.width ~/ 2) * 4;
      expect(bytes.getUint8(position), 0x24);
      expect(bytes.getUint8(position + 1), 0x86);
      expect(bytes.getUint8(position + 2), 0x3A);
      image.dispose();
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          '$platform $size $brightness follows drag, restores and dismisses',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = size;
            addTearDown(tester.view.reset);
            await mount(tester, brightness: brightness);
            expect(offset(tester), 1);
            await checkOriginPaint(tester);
            await tester.pump(const Duration(milliseconds: 120));
            expect(offset(tester), inExclusiveRange(0, 1));
            await tester.pumpAndSettle();
            final gesture = await tester.startGesture(
              Offset(size.width / 2, size.height * .3),
            );
            await gesture.moveBy(const Offset(0, 24));
            await gesture.moveBy(Offset(0, size.height * .12));
            await tester.pump();
            final dragged = offset(tester);
            expect(dragged, inExclusiveRange(.1, .22));
            await checkOriginPaint(tester);
            await gesture.cancel();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));
            expect(offset(tester), lessThan(dragged));
            await tester.pumpAndSettle();
            expect(offset(tester), 0);
            await tester.timedDrag(
              find.byKey(surfaceKey),
              Offset(0, size.height * .45),
              const Duration(seconds: 1),
            );
            await tester.pump();
            expect(offset(tester), greaterThan(.3));
            await tester.pump(const Duration(milliseconds: 70));
            await checkOriginPaint(tester);
            await tester.pumpAndSettle();
            expect(find.byKey(surfaceKey), findsNothing);
            expect(navigator.currentState!.canPop(), isFalse);
            expect(tester.takeException(), isNull);
          },
          variant: TargetPlatformVariant.only(platform),
        );
      }
    }
  }

  testWidgets('short slow drag rebounds; upward drag does not dismiss', (
    tester,
  ) async {
    await mount(tester);
    await tester.pumpAndSettle();
    await tester.timedDrag(
      find.byKey(surfaceKey),
      const Offset(0, 70),
      const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    expect(offset(tester), 0);
    await tester.fling(find.byKey(surfaceKey), const Offset(0, -120), 1200);
    await tester.pumpAndSettle();
    expect(offset(tester), 0);
  });

  testWidgets('fast downward fling dismisses before distance threshold', (
    tester,
  ) async {
    await mount(tester);
    await tester.pumpAndSettle();
    await tester.fling(find.byKey(surfaceKey), const Offset(0, 95), 1100);
    await tester.pumpAndSettle();
    expect(find.byKey(surfaceKey), findsNothing);
  });

  for (final physics in [
    const ClampingScrollPhysics(),
    const BouncingScrollPhysics(),
  ]) {
    testWidgets(
      '$physics preserves lyric scrolling and hands top pull to page',
      (tester) async {
        final scroll = ScrollController(initialScrollOffset: 450);
        addTearDown(scroll.dispose);
        await mount(
          tester,
          content: ListView.builder(
            controller: scroll,
            physics: physics,
            itemCount: 60,
            itemExtent: 64,
            itemBuilder: (_, index) => Text('line $index'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.timedDrag(
          find.byType(ListView),
          const Offset(0, 90),
          const Duration(seconds: 1),
        );
        await tester.pumpAndSettle();
        expect(scroll.offset, lessThan(450));
        expect(offset(tester), 0);
        scroll.jumpTo(0);
        await tester.pump();
        await tester.timedDrag(
          find.byType(ListView),
          const Offset(0, 320),
          const Duration(seconds: 1),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(surfaceKey), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('horizontal cover paging does not close player', (tester) async {
    final pages = PageController();
    addTearDown(pages.dispose);
    await mount(
      tester,
      content: PageView(
        controller: pages,
        children: const [Text('cover'), Text('lyrics')],
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(-650, 0));
    await tester.pumpAndSettle();
    expect(pages.page, 1);
    expect(offset(tester), 0);
  });

  testWidgets('pop guard prevents dragging page away', (tester) async {
    await mount(tester, blocked: true);
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(surfaceKey), const Offset(0, 350));
    await tester.pumpAndSettle();
    expect(offset(tester), 0);
  });

  testWidgets('predictive back cancels and completes without a jump', (
    tester,
  ) async {
    await mount(tester);
    await tester.pumpAndSettle();
    Future<void> back(String method, [double progress = 0]) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/backgesture',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, {
            'touchOffset': [5.0 + progress * 300, 300.0],
            'progress': progress,
            'swipeEdge': 0,
          }),
        ),
        (_) {},
      );
      await tester.pump();
    }

    await back('startBackGesture');
    await back('updateBackGestureProgress', .35);
    expect(offset(tester), closeTo(.35, .001));
    await checkOriginPaint(tester);
    await back('cancelBackGesture');
    await tester.pumpAndSettle();
    expect(offset(tester), 0);
    expect(navigator.currentState!.userGestureInProgress, isFalse);
    await back('startBackGesture');
    await back('updateBackGestureProgress', .45);
    await back('commitBackGesture');
    expect(offset(tester), closeTo(.45, .001));
    await tester.pumpAndSettle();
    expect(find.byKey(surfaceKey), findsNothing);
    expect(navigator.currentState!.userGestureInProgress, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'lyric auto-scroll cannot end predictive back $size $brightness',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.reset);
          final scroll = ScrollController(initialScrollOffset: 150);
          addTearDown(scroll.dispose);
          await mount(
            tester,
            brightness: brightness,
            content: ListView.builder(
              controller: scroll,
              itemCount: 100,
              itemExtent: 60,
              itemBuilder: (_, index) => Text('lyric $index'),
            ),
          );
          await tester.pumpAndSettle();
          for (final commit in [false, true]) {
            await sendBack(tester, 'startBackGesture');
            for (final progress in [.12, .28, .45]) {
              await sendBack(tester, 'updateBackGestureProgress', progress);
              scroll.jumpTo(scroll.offset + 20);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 80));
              expect(
                offset(tester),
                closeTo(progress, .001),
                reason:
                    'lyric scroll completion must not settle a system gesture',
              );
              expect(navigator.currentState!.userGestureInProgress, isTrue);
              await checkOriginPaint(tester);
            }
            await sendBack(
              tester,
              commit ? 'commitBackGesture' : 'cancelBackGesture',
            );
            await tester.pumpAndSettle();
            expect(navigator.currentState!.userGestureInProgress, isFalse);
            if (commit) {
              expect(find.byKey(surfaceKey), findsNothing);
            } else {
              expect(offset(tester), 0);
            }
          }
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('lyric auto-scroll cannot end a full-page pull $platform', (
      tester,
    ) async {
      final scroll = ScrollController(initialScrollOffset: 100);
      addTearDown(scroll.dispose);
      const handle = ValueKey('pull-area');
      await mount(
        tester,
        content: Column(
          children: [
            const SizedBox(key: handle, height: 120, width: double.infinity),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                itemCount: 100,
                itemExtent: 60,
                itemBuilder: (_, index) => Text('lyric $index'),
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(handle)),
      );
      await gesture.moveBy(const Offset(0, 24));
      await gesture.moveBy(const Offset(0, 160));
      await tester.pump();
      final dragged = offset(tester);
      scroll.jumpTo(140);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(offset(tester), dragged);
      await gesture.moveBy(const Offset(0, 100));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(surfaceKey), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(platform));
  }

  for (final physics in [
    const ClampingScrollPhysics(),
    const BouncingScrollPhysics(),
  ]) {
    testWidgets('only the owning scrollable can end an edge pull $physics', (
      tester,
    ) async {
      final pulling = ScrollController();
      final other = ScrollController(initialScrollOffset: 100);
      addTearDown(pulling.dispose);
      addTearDown(other.dispose);
      const edge = ValueKey('owning-scroll');
      Widget list(ScrollController controller, {Key? key}) => ListView.builder(
        key: key,
        controller: controller,
        physics: physics,
        itemCount: 100,
        itemExtent: 60,
        itemBuilder: (_, index) => Text('line $index'),
      );
      await mount(
        tester,
        content: Column(
          children: [
            SizedBox(height: 200, child: list(pulling, key: edge)),
            Expanded(child: list(other)),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(edge)),
      );
      await gesture.moveBy(const Offset(0, 24));
      await gesture.moveBy(const Offset(0, 150));
      await tester.pump();
      final dragged = offset(tester);
      expect(dragged, greaterThan(.2));
      other.jumpTo(160);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(offset(tester), dragged);
      await gesture.moveBy(const Offset(0, 100));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(surfaceKey), findsNothing);
    });
  }

  testWidgets('a popup covering an active pull cannot leave player displaced', (
    tester,
  ) async {
    await mount(tester);
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(surfaceKey)),
    );
    await gesture.moveBy(const Offset(0, 24));
    await gesture.moveBy(const Offset(0, 160));
    await tester.pump();
    final popup = showDialog<void>(
      context: tester.element(find.byKey(surfaceKey)),
      builder: (_) => const AlertDialog(content: Text('covering popup')),
    );
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await popup;
    expect(offset(tester), 0);
    await tester.drag(find.byKey(surfaceKey), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.byKey(surfaceKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('system back during an active pull never resurrects route', (
    tester,
  ) async {
    await mount(tester);
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(surfaceKey)),
    );
    await gesture.moveBy(const Offset(0, 90));
    await gesture.moveBy(const Offset(0, 70));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 90));
    await gesture.moveBy(const Offset(0, -40));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(surfaceKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android uses all four native window corner radii', (
    tester,
  ) async {
    const channel = MethodChannel('cc.baka.music/screen');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => [42.0, 40.0, 32.0, 30.0],
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await mount(tester);
    await tester.pumpAndSettle();
    expect(corners(tester), BorderRadius.zero);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(surfaceKey)),
    );
    await gesture.moveBy(const Offset(0, 24));
    await gesture.moveBy(const Offset(0, 100));
    await tester.pump();
    expect(
      tester
          .widget<ClipRRect>(find.byKey(const ValueKey('player-page-corners')))
          .borderRadius,
      const BorderRadius.only(
        topLeft: Radius.circular(42),
        topRight: Radius.circular(40),
        bottomRight: Radius.circular(32),
        bottomLeft: Radius.circular(30),
      ),
    );
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(corners(tester), BorderRadius.zero);
  });

  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    for (final brightness in Brightness.values) {
      for (final reduceMotion in [false, true]) {
        testWidgets(
          'native corners never clip fullscreen $size $brightness reduceMotion=$reduceMotion',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = size;
            addTearDown(tester.view.reset);
            const channel = MethodChannel('cc.baka.music/screen');
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              channel,
              (_) async => [42.0, 40.0, 32.0, 30.0],
            );
            addTearDown(
              () => tester.binding.defaultBinaryMessenger
                  .setMockMethodCallHandler(channel, null),
            );
            await mount(
              tester,
              brightness: brightness,
              reduceMotion: reduceMotion,
            );
            if (!reduceMotion) {
              await tester.pump(const Duration(milliseconds: 120));
              expect(offset(tester), inExclusiveRange(0, 1));
              expect(corners(tester), nativeCorners);
            }
            await tester.pumpAndSettle();
            expect(corners(tester), BorderRadius.zero);
            await checkCornerPaint(tester);
            final gesture = await tester.startGesture(
              tester.getCenter(find.byKey(surfaceKey)),
            );
            await gesture.moveBy(const Offset(0, 20));
            await gesture.moveBy(Offset(0, size.height * .01));
            await tester.pump();
            expect(corners(tester), nativeCorners);
            await gesture.moveBy(Offset(0, 1 - offset(tester) * size.height));
            await tester.pump();
            expect(offset(tester) * size.height, closeTo(1, .001));
            expect(corners(tester), nativeCorners);
            await gesture.cancel();
            await tester.pumpAndSettle();
            expect(corners(tester), BorderRadius.zero);
            await checkCornerPaint(tester);
            await tester.binding.handlePopRoute();
            if (!reduceMotion) {
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 100));
              expect(offset(tester), inExclusiveRange(0, 1));
              expect(corners(tester), nativeCorners);
            }
            await tester.pumpAndSettle();
            expect(find.byKey(surfaceKey), findsNothing);
            await checkOriginPaint(tester);
          },
          variant: TargetPlatformVariant.only(TargetPlatform.android),
        );
      }
    }
  }

  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'predictive player exit never leaves origin clipped $size $brightness',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.reset);
          await mount(tester, brightness: brightness);
          await tester.pumpAndSettle();
          await sendBack(tester, 'startBackGesture');
          await sendBack(tester, 'updateBackGestureProgress', .45);
          await sendBack(tester, 'cancelBackGesture');
          await tester.pumpAndSettle();
          expect(navigator.currentState!.userGestureInProgress, isFalse);
          await checkCornerPaint(tester);
          await sendBack(tester, 'startBackGesture');
          await sendBack(tester, 'updateBackGestureProgress', .65);
          await sendBack(tester, 'commitBackGesture');
          await tester.pumpAndSettle();
          expect(find.byKey(surfaceKey), findsNothing);
          expect(navigator.currentState!.userGestureInProgress, isFalse);
          await checkCornerPaint(tester, expectedColor: originColor);
          await tester.pump(const Duration(seconds: 1));
          await checkCornerPaint(tester, expectedColor: originColor);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }

  testWidgets('reduced motion and system back retain origin', (tester) async {
    await mount(tester, reduceMotion: true);
    expect(offset(tester), 0);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(surfaceKey), findsNothing);
    await checkOriginPaint(tester);
  });
}
