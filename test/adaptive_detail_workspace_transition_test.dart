import 'dart:ui' show ImageByteFormat;

import 'package:baka_music/ui/adaptive/adaptive_detail_workspace.dart';
import 'package:flutter/material.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _masterColor = Color(0xff1a3264);
const _detailColor = Color(0xff32641a);
const _emptyColor = Color(0xffff00ff);
const _captureKey = ValueKey('workspace-frame');
const _masterKey = ValueKey('master-pane');
const _detailKey = ValueKey('detail-pane');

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

Future<void> _mount(
  WidgetTester tester,
  TargetPlatform platform, {
  Size size = const Size(390, 844),
  WidgetBuilder? detailBuilder,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    RepaintBoundary(
      key: _captureKey,
      child: MaterialApp(
        theme: ThemeData(
          platform: platform,
          pageTransitionsTheme: appPageTransitionsTheme,
        ),
        home: ColoredBox(
          color: Colors.yellow,
          child: AdaptiveDetailWorkspace(
            active: true,
            emptyBuilder: (_) => const ColoredBox(color: _emptyColor),
            masterBuilder: (context) => Material(
              key: _masterKey,
              color: _masterColor,
              child: Align(
                alignment: Alignment.topLeft,
                child: TextButton(
                  onPressed: () => DetailWorkspaceScope.maybeOf(context)!.open(
                    'playlist',
                    detailBuilder ?? (_) => const _DetailPane(),
                  ),
                  child: const Text('Open playlist'),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _checkTransitionFrames(WidgetTester tester, String phase) async {
  for (var frame = 0; frame < 36; frame++) {
    // Pure colors exclude cover fetching, palettes and database loading. Both
    // edges and the center must show the origin or incoming detail, never the
    // magenta placeholder / yellow backdrop / Material's light transition fill.
    expect(
      await _frameReds(tester),
      everyElement(lessThan(0x80)),
      reason: 'Unexpected intermediate surface on $phase frame $frame',
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  testWidgets('detail back forwarding respects an in-page popup veto', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var attempts = 0;
    await _mount(
      tester,
      TargetPlatform.android,
      detailBuilder: (_) => PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) attempts++;
        },
        child: const Scaffold(
          backgroundColor: _detailColor,
          body: Align(
            alignment: Alignment.topLeft,
            child: Text('Retained dialog owner'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open playlist'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await _checkTransitionFrames(tester, 'blocked detail back');
    await tester.pumpAndSettle();
    expect(find.text('Retained dialog owner'), findsOneWidget);
    expect(attempts, 1);
  });

  for (final (platform, size) in [
    (TargetPlatform.android, const Size(390, 844)),
    (TargetPlatform.iOS, const Size(390, 844)),
    (TargetPlatform.windows, const Size(390, 844)),
    (TargetPlatform.android, const Size(844, 390)),
  ]) {
    testWidgets(
      'local detail entry and exit keep an underlay ($platform $size)',
      (tester) async {
        addTearDown(tester.view.reset);
        await _mount(tester, platform, size: size);
        final master = tester.element(find.byKey(_masterKey));
        expect(await _frameReds(tester), everyElement(0x1a));
        await tester.tap(find.text('Open playlist'));
        await tester.pump();
        expect(find.byKey(_masterKey), findsOneWidget);
        expect(find.text('Open playlist').hitTestable(), findsNothing);
        await _checkTransitionFrames(tester, 'entry');
        await tester.pumpAndSettle();
        expect(await _frameReds(tester), everyElement(0x32));
        expect(find.byKey(_masterKey), findsNothing);

        await tester.binding.handlePopRoute();
        await tester.pump();
        await _checkTransitionFrames(tester, 'exit');
        await tester.pumpAndSettle();
        expect(await _frameReds(tester), everyElement(0x1a));
        expect(tester.element(find.byKey(_masterKey)), same(master));
        expect(find.text('Open playlist').hitTestable(), findsOneWidget);
        expect(find.byKey(_detailKey), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('nested routes leave the compact master covered', (tester) async {
    addTearDown(tester.view.reset);
    await _mount(tester, TargetPlatform.android);
    await tester.tap(find.text('Open playlist'));
    await tester.pumpAndSettle();
    final detail = tester.element(find.byKey(_detailKey));
    await tester.tap(find.text('Nested'));
    await tester.pump();
    expect(find.byKey(_masterKey), findsNothing);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byKey(_masterKey), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.element(find.byKey(_detailKey)), same(detail));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'interactive back cancellation and completion retain the underlay',
    (tester) async {
      addTearDown(tester.view.reset);
      await _mount(tester, TargetPlatform.iOS);
      await tester.tap(find.text('Open playlist'));
      await tester.pumpAndSettle();
      final detail = tester.element(find.byKey(_detailKey));
      final gesture = await tester.startGesture(const Offset(1, 422));
      await gesture.moveBy(const Offset(100, 0));
      await tester.pump(const Duration(milliseconds: 200));
      expect(Navigator.of(detail).userGestureInProgress, isTrue);
      expect(find.byKey(_masterKey), findsOneWidget);
      expect(await _frameReds(tester), everyElement(lessThan(0x80)));
      await gesture.up();
      await _checkTransitionFrames(tester, 'cancelled back');
      await tester.pumpAndSettle();
      expect(tester.element(find.byKey(_detailKey)), same(detail));
      expect(find.byKey(_masterKey), findsNothing);

      final complete = await tester.startGesture(const Offset(1, 422));
      await complete.moveBy(const Offset(300, 0));
      await tester.pump(const Duration(milliseconds: 200));
      expect(await _frameReds(tester), everyElement(lessThan(0x80)));
      await complete.up();
      await _checkTransitionFrames(tester, 'completed back');
      await tester.pumpAndSettle();
      expect(find.byKey(_detailKey), findsNothing);
      expect(find.text('Open playlist').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('replacing an entering selection keeps the current transition', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await _mount(tester, TargetPlatform.android);
    final master = tester.element(find.byKey(_masterKey));
    await tester.tap(find.text('Open playlist'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    DetailWorkspaceScope.maybeOf(master)!
        .open('replacement', (_) => const _DetailPane());
    await tester.pump();
    // The retiring route finishes before its replacement. Its completion must
    // not detach the current animation or hide the active entry's underlay.
    expect(find.byKey(_masterKey), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 160));
    expect(find.byKey(_masterKey), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(_detailKey), findsOneWidget);
    expect(find.byKey(_masterKey), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(_detailKey), findsNothing);
    expect(find.text('Open playlist').hitTestable(), findsOneWidget);
    expect(await _frameReds(tester), everyElement(0x1a));
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposing an entering detail releases transition listeners', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await _mount(tester, TargetPlatform.android);
    await tester.tap(find.text('Open playlist'));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

class _DetailPane extends StatelessWidget {
  const _DetailPane();

  @override
  Widget build(BuildContext context) => Scaffold(
    key: _detailKey,
    backgroundColor: _detailColor,
    body: Align(
      alignment: Alignment.topLeft,
      child: TextButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(
              backgroundColor: _detailColor,
              body: SizedBox.expand(),
            ),
          ),
        ),
        child: const Text('Nested'),
      ),
    ),
  );
}
