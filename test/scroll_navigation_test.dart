import 'dart:ui' as ui;

import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/ui/shell/scroll_navigation.dart';
import 'package:baka_music/ui/shell/workspace_page_scaffold.dart';
import 'package:baka_music/widgets/glass_dock.dart';
import 'package:baka_music/ui/appearance.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('only a user pull past the top reveals the navigation dock', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    final context = tester.element(find.byType(SizedBox).first);
    final controller = ScrollNavigationController()..value = false;
    addTearDown(controller.dispose);
    final metrics = FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 100,
      pixels: 0,
      viewportDimension: 500,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 1,
    );
    controller.onNotification(
      OverscrollNotification(
        metrics: metrics,
        context: context,
        overscroll: -12,
      ),
    );
    expect(controller.value, isFalse);
    controller.onNotification(
      OverscrollNotification(
        metrics: metrics,
        context: context,
        overscroll: 12,
        dragDetails: DragUpdateDetails(
          delta: const Offset(0, -12),
          globalPosition: Offset.zero,
        ),
      ),
    );
    expect(controller.value, isFalse);
    controller.onNotification(
      OverscrollNotification(
        metrics: metrics,
        context: context,
        overscroll: -12,
        dragDetails: DragUpdateDetails(
          delta: const Offset(0, 12),
          globalPosition: Offset.zero,
        ),
      ),
    );
    expect(controller.value, isTrue);
  });
  for (final dark in [false, true]) {
    testWidgets(
      'dock paints pressed and dragged indicator overflow dark=$dark',
      (tester) async {
        final controller = ScrollNavigationController();
        addTearDown(controller.dispose);
        final boundaryKey = GlobalKey();
        var selected = 0;
        await tester.pumpWidget(
          MiuixTheme(
            data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: RepaintBoundary(
                    key: boundaryKey,
                    child: ColoredBox(
                      color: dark ? Colors.black : Colors.white,
                      child: SizedBox(
                        width: 432,
                        height: 224,
                        child: Center(
                          child: SizedBox(
                            width: 360,
                            child: StatefulBuilder(
                              builder: (context, setState) =>
                                  ScrollNavigationDock(
                                    controller: controller,
                                    hasPlayer: true,
                                    icon: GlassNavigationBar.icons[selected],
                                    label: GlassNavigationBar.labels[selected],
                                    navigation: GlassNavigationBar(
                                      index: selected,
                                      onSelected: (index) =>
                                          setState(() => selected = index),
                                    ),
                                    player: const SizedBox(height: 64),
                                  ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final bar = tester.getRect(find.byType(GlassNavigationBar));
        final first = tester.getCenter(find.byIcon(Icons.home_rounded));
        final last = tester.getCenter(find.byIcon(Icons.settings_rounded));
        // Sample actual paint beyond the top, bottom and outer edge of each end
        // tab. Transform geometry alone would pass even with an ancestor clip.
        final points = [
          Offset(first.dx, bar.top - 4),
          Offset(first.dx, bar.bottom + 3),
          Offset(bar.left - 4, bar.center.dy),
          Offset(last.dx, bar.top - 4),
          Offset(last.dx, bar.bottom + 3),
          Offset(bar.right + 3, bar.center.dy),
        ];
        Future<List<int>> pixels() async => (await tester.runAsync(() async {
          final boundary =
              boundaryKey.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await boundary.toImage();
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            return points.map((point) {
              final local = boundary.globalToLocal(point);
              final offset =
                  (local.dy.floor() * image.width + local.dx.floor()) * 4;
              return bytes.getUint8(offset) +
                  bytes.getUint8(offset + 1) +
                  bytes.getUint8(offset + 2);
            }).toList();
          } finally {
            image.dispose();
          }
        }))!;
        final resting = await pixels();
        Future<void> expectOverflow(int start) async {
          final pressed = await pixels();
          for (var i = start; i < start + 3; i++) {
            expect(
              (pressed[i] - resting[i]).abs(),
              greaterThan(20),
              reason:
                  'pressed indicator must paint outside the bar at ${points[i]}',
            );
          }
        }

        final gesture = await tester.startGesture(first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 180));
        await expectOverflow(0);
        await gesture.moveTo(last);
        await tester.pump();
        await expectOverflow(3);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(selected, 3);
        final released = await pixels();
        for (var i = 0; i < points.length; i++) {
          expect(released[i], closeTo(resting[i], 3));
        }

        controller.value = false;
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('collapsed-navigation')));
        await tester.pumpAndSettle();
        final afterExpand = await tester.startGesture(last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 180));
        await expectOverflow(3);
        await afterExpand.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('selected icon travels left on one continuous glass surface', (
    tester,
  ) async {
    final controller = ScrollNavigationController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MiuixTheme(
        data: MiuixThemeData.light(),
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: 360,
                child: ScrollNavigationDock(
                  controller: controller,
                  hasPlayer: true,
                  icon: Icons.settings_rounded,
                  label: '设置',
                  navigation: GlassNavigationBar(index: 3, onSelected: (_) {}),
                  player: const SizedBox(
                    key: ValueKey('morph-player'),
                    height: 64,
                    width: double.infinity,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final selected = find.byIcon(Icons.settings_rounded);
    final origin = tester.getCenter(selected);
    final player = find.byKey(const ValueKey('morph-player'));
    final playerOrigin = tester.getRect(player);
    controller.value = false;
    await tester.pump();
    expect(tester.getCenter(selected), origin);
    await tester.pump(const Duration(milliseconds: 60));
    final middle = tester.getCenter(selected);
    expect(middle.dx, lessThan(origin.dx));
    expect(middle.dy, origin.dy);
    expect(find.byType(GlassDockSurface), findsOneWidget);
    final playerMiddle = tester.getRect(player);
    expect(playerMiddle.left, greaterThan(playerOrigin.left));
    expect(playerMiddle.top, greaterThan(playerOrigin.top));
    expect(playerMiddle.width, lessThan(playerOrigin.width));
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      final playerFrame = tester.getRect(player);
      expect(
        (playerFrame.left - playerOrigin.left) / 72,
        closeTo((playerFrame.top - playerOrigin.top) / 64, .001),
        reason: 'player moves right and down together at frame $frame',
      );
    }
    await tester.pumpAndSettle();
    final surface = tester.getRect(
      find.byKey(const ValueKey('navigation-collapse-surface')),
    );
    expect(tester.getCenter(selected), surface.center);
    expect(middle.dx, greaterThan(surface.center.dx));
    expect(find.byType(GlassDockSurface), findsOneWidget);
    expect(tester.takeException(), isNull);
    addTearDown(
      () => AppearanceSettings.instance.value = const AppearanceOptions(),
    );
    AppearanceSettings.instance.value = const AppearanceOptions(
      autoCollapseNavigation: false,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .getSize(find.byKey(const ValueKey('navigation-collapse-surface')))
          .width,
      360,
    );
    controller.value = false;
    await tester.pumpAndSettle();
    expect(
      tester
          .getSize(find.byKey(const ValueKey('navigation-collapse-surface')))
          .width,
      360,
    );
    AppearanceSettings.instance.value = const AppearanceOptions();
    await tester.pumpAndSettle();
    expect(controller.value, isTrue);
    controller.value = false;
    await tester.pumpAndSettle();
    expect(
      tester
          .getSize(find.byKey(const ValueKey('navigation-collapse-surface')))
          .width,
      64,
    );
  });

  testWidgets(
    'empty playback keeps navigation expanded across playback changes',
    (tester) async {
      final controller = ScrollNavigationController();
      final hasPlayer = ValueNotifier(false);
      addTearDown(controller.dispose);
      addTearDown(hasPlayer.dispose);
      await tester.pumpWidget(
        MiuixTheme(
          data: MiuixThemeData.light(),
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: 360,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: hasPlayer,
                    builder: (context, present, _) => ScrollNavigationDock(
                      controller: controller,
                      hasPlayer: present,
                      icon: Icons.music_note_rounded,
                      label: '音乐',
                      navigation: const SizedBox(
                        height: 64,
                        width: double.infinity,
                        child: Text('tabs'),
                      ),
                      player: present
                          ? const SizedBox(
                              height: 64,
                              width: double.infinity,
                              child: Text('audio'),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      controller.value = false;
      await tester.pumpAndSettle();
      expect(find.text('tabs').hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('collapsed-navigation')), findsNothing);
      hasPlayer.value = true;
      await tester.pumpAndSettle();
      expect(find.text('tabs').hitTestable(), findsOneWidget);
      expect(tester.getSize(find.byType(ScrollNavigationDock)).height, 128);
      controller.value = false;
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(ScrollNavigationDock)).height, 64);
      expect(
        find.byKey(const ValueKey('collapsed-navigation')).hitTestable(),
        findsOneWidget,
      );
      hasPlayer.value = false;
      await tester.pumpAndSettle();
      expect(find.text('tabs').hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('collapsed-navigation')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ignores programmatic and horizontal scroll and filters small reversals',
    (tester) async {
      await tester.pumpWidget(const SizedBox());
      final controller = ScrollNavigationController();
      addTearDown(controller.dispose);
      void update(
        double delta, {
        bool drag = true,
        AxisDirection axis = AxisDirection.down,
      }) {
        controller.onNotification(
          ScrollUpdateNotification(
            metrics: FixedScrollMetrics(
              minScrollExtent: 0,
              maxScrollExtent: 1000,
              pixels: 200,
              viewportDimension: 400,
              axisDirection: axis,
              devicePixelRatio: 1,
            ),
            context: tester.element(find.byType(SizedBox)),
            scrollDelta: delta,
            dragDetails: drag
                ? DragUpdateDetails(globalPosition: Offset.zero)
                : null,
          ),
        );
      }

      update(100, drag: false);
      update(100, axis: AxisDirection.right);
      expect(controller.value, isTrue);
      update(20);
      expect(controller.value, isTrue);
      update(10);
      expect(controller.value, isFalse);
      update(-8);
      expect(controller.value, isFalse);
      update(-10);
      expect(controller.value, isTrue);
      update(40);
      controller.reveal();
      expect(controller.value, isTrue);
    },
  );

  for (final reduced in [false, true]) {
    testWidgets('scroll compacts navigation beside player reduced=$reduced', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MiuixTheme(
          data: MiuixThemeData.light(),
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!,
            ),
            home: LocalWorkspaceShell(
              miniPlayer: const SizedBox(height: 56, child: Text('player')),
              pageBuilder: (context, index, select) => WorkspacePageScaffold(
                title: 'Page $index',
                subtitle: 'Music',
                content: (padding) => ListView.builder(
                  padding: padding,
                  itemCount: 100,
                  itemBuilder: (_, index) =>
                      SizedBox(height: 64, child: Text('Track $index')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final navigation = find.byType(ScrollNavigationDock);
      final expandedHeight = tester.getSize(navigation).height;
      final surface = find.byKey(const ValueKey('navigation-collapse-surface'));
      final expandedSurface = tester.getRect(surface);
      final playerTop = tester.getTopLeft(find.text('player')).dy;
      final gesture = await tester.startGesture(const Offset(180, 480));
      await gesture.moveBy(const Offset(0, -90));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      if (!reduced) {
        final shrinkingSurface = tester.getRect(surface);
        expect(shrinkingSurface.left, expandedSurface.left);
        expect(shrinkingSurface.bottom, expandedSurface.bottom);
        expect(shrinkingSurface.height, expandedSurface.height);
        expect(shrinkingSurface.width, greaterThan(64));
        expect(shrinkingSurface.width, lessThan(expandedSurface.width));
        expect(tester.getSize(navigation).height, greaterThan(0));
        expect(
          tester.getSize(navigation).height,
          lessThanOrEqualTo(expandedHeight),
        );
        final dock = tester.widget<ScrollNavigationDock>(navigation);
        final intermediate = tester.getRect(navigation);
        dock.controller.reveal();
        await tester.pump();
        expect(tester.getRect(navigation), intermediate);
        expect(tester.getRect(surface), shrinkingSurface);
        await tester.pump(const Duration(milliseconds: 60));
        expect(
          tester.getRect(surface).width,
          greaterThan(shrinkingSurface.width),
        );
        dock.controller.value = false;
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getSize(navigation).height, 64);
      expect(tester.getRect(surface).left, expandedSurface.left);
      expect(tester.getRect(surface).bottom, expandedSurface.bottom);
      expect(tester.getSize(surface), const Size(64, 64));
      final logo = find.byKey(const ValueKey('collapsed-navigation'));
      expect(logo.hitTestable(), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(GlassNavigationBar),
          matching: find.byIcon(Icons.home_rounded),
        ),
        findsOneWidget,
      );
      expect(
        tester.getRect(logo).right,
        lessThan(tester.getRect(find.text('player')).left),
      );
      expect(tester.getTopLeft(find.text('player')).dy, greaterThan(playerTop));
      expect(find.text('player').hitTestable(), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(tester.getSize(navigation).height, expandedHeight);
      await tester.drag(find.byType(ListView), const Offset(0, -90));
      await tester.pumpAndSettle();
      await tester.tap(logo);
      await tester.pumpAndSettle();
      expect(tester.getSize(navigation).height, expandedHeight);
      expect(tester.takeException(), isNull);
    });
  }
}
