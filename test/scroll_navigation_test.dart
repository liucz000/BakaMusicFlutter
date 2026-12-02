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
  for (final dark in [false, true]) {
    testWidgets('selected glass edge remains painted after folding dark=$dark', (
      tester,
    ) async {
      final controller = ScrollNavigationController();
      addTearDown(controller.dispose);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        MiuixTheme(
          data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: RepaintBoundary(
                  key: boundary,
                  child: ColoredBox(
                    color: const Color(0xff387ca8),
                    child: SizedBox(
                      width: 400,
                      height: 240,
                      child: Center(
                        child: SizedBox(
                          width: 360,
                          child: ScrollNavigationDock(
                            controller: controller,
                            hasPlayer: true,
                            icon: Icons.home_rounded,
                            label: 'Home',
                            navigation: GlassNavigationBar(
                              index: 0,
                              onSelected: (_) {},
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
      );
      Future<void> expectBrightEdge(Finder capsule) async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final box = tester.renderObject<RenderBox>(capsule);
        final top = box.localToGlobal(
          Offset(box.size.width / 2, 0),
          ancestor: render,
        );
        await tester.runAsync(() async {
          final image = await render.toImage();
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            double brightness(int y) {
              final offset = (y * image.width + top.dx.floor()) * 4;
              return (bytes.getUint8(offset) +
                      bytes.getUint8(offset + 1) +
                      bytes.getUint8(offset + 2)) /
                  3;
            }

            expect(
              brightness(top.dy.floor()),
              greaterThan(brightness(top.dy.floor() + 3) + 3),
              reason:
                  'the white glass edge must be visible above the capsule fill',
            );
          } finally {
            image.dispose();
          }
        });
      }

      await tester.pumpAndSettle();
      final indicator = find.descendant(
        of: find.byKey(const ValueKey('dock-indicator-transform')),
        matching: find.byType(DecoratedBox),
      );
      final expandedDecoration = tester
          .widget<DecoratedBox>(indicator)
          .decoration;
      await expectBrightEdge(indicator);
      controller.value = false;
      await tester.pumpAndSettle();
      final compact = find.byKey(const ValueKey('collapsed-navigation-inset'));
      expect(
        tester.widget<DecoratedBox>(compact).decoration,
        expandedDecoration,
      );
      await expectBrightEdge(compact);
      expect(tester.takeException(), isNull);
    });
  }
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
      'glass tint stays continuous across opacity endpoints dark=$dark',
      (tester) async {
        final controller = ScrollNavigationController();
        addTearDown(controller.dispose);
        final boundary = GlobalKey();
        await tester.pumpWidget(
          MiuixTheme(
            data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
            child: MaterialApp(
              home: Center(
                child: RepaintBoundary(
                  key: boundary,
                  child: SizedBox(
                    width: 400,
                    height: 240,
                    child: ColoredBox(
                      color: const Color(0xff387ca8),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: SizedBox(
                          width: 360,
                          child: BackdropGroup(
                            child: ScrollNavigationDock(
                              controller: controller,
                              hasPlayer: true,
                              icon: Icons.home_rounded,
                              label: 'Home',
                              navigation: GlassNavigationBar(
                                index: 0,
                                onSelected: (_) {},
                              ),
                              player: const GlassDockSurface(
                                child: SizedBox(height: 64),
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
        Future<List<int>> sample([int y = 208]) async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          return (await tester.runAsync(() async {
            final image = await render.toImage();
            try {
              final bytes = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              final offset = (y * image.width + 300) * 4;
              return List.generate(3, (i) => bytes.getUint8(offset + i));
            } finally {
              image.dispose();
            }
          }))!;
        }

        controller.value = false;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
        final before = await sample();
        await tester.pump(const Duration(milliseconds: 19));
        final lastFade = await sample();
        await tester.pump(const Duration(milliseconds: 1));
        final opaque = await sample();
        await tester.pumpAndSettle();
        final settled = await sample();
        for (var i = 0; i < 3; i++) {
          expect((before[i] - lastFade[i]).abs(), lessThanOrEqualTo(3));
          expect(
            (lastFade[i] - opaque[i]).abs(),
            lessThanOrEqualTo(3),
            reason:
                'glass color must not jump when opacity releases its saveLayer',
          );
          expect(
            (opaque[i] - settled[i]).abs(),
            lessThanOrEqualTo(3),
            reason:
                'retiring outgoing glass must not change the surviving tint',
          );
        }
        controller.reveal();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        final beforeExpanded = await sample(144);
        await tester.pump(const Duration(milliseconds: 19));
        final lastExpandedFade = await sample(144);
        await tester.pump(const Duration(milliseconds: 1));
        final expandedOpaque = await sample(144);
        await tester.pumpAndSettle();
        final expandedSettled = await sample(144);
        for (var i = 0; i < 3; i++) {
          expect(
            (beforeExpanded[i] - lastExpandedFade[i]).abs(),
            lessThanOrEqualTo(3),
          );
          expect(
            (lastExpandedFade[i] - expandedOpaque[i]).abs(),
            lessThanOrEqualTo(3),
          );
          expect(
            (expandedOpaque[i] - expandedSettled[i]).abs(),
            lessThanOrEqualTo(3),
          );
        }
        // Do not keep scheduling frames for spring tails below a screen pixel.
        controller.value = false;
        await tester.pump();
        var settlingFrames = 0;
        while (tester.binding.transientCallbackCount > 0 &&
            settlingFrames < 60) {
          await tester.pump(const Duration(milliseconds: 16));
          settlingFrames++;
        }
        expect(settlingFrames, lessThanOrEqualTo(30));
        expect(tester.getSize(find.byType(ScrollNavigationDock)).height, 64);
      },
    );
  }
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

  for (final dark in [false, true]) {
    for (final landscape in [false, true]) {
      for (final expanding in [false, true]) {
        testWidgets(
          'Halcyon directional scale/fade, interruption and stable children expanding=$expanding dark=$dark landscape=$landscape',
          (tester) async {
            tester.view.physicalSize = landscape
                ? const Size(844, 390)
                : const Size(390, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final controller = ScrollNavigationController();
            addTearDown(controller.dispose);
            var playerBuilds = 0;
            var playerLayouts = 0;
            await tester.pumpWidget(
              MiuixTheme(
                data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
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
                          label: 'Settings',
                          navigation: GlassNavigationBar(
                            index: 3,
                            onSelected: (_) {},
                          ),
                          player: Builder(
                            builder: (context) {
                              final expandedPlayer =
                                  DockCollapseScope.of(context) == 0;
                              playerBuilds++;
                              return LayoutBuilder(
                                builder: (context, constraints) {
                                  if (expandedPlayer) playerLayouts++;
                                  return const SizedBox(
                                    height: 64,
                                    child: Text('audio'),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            if (expanding) {
              controller.value = false;
              await tester.pumpAndSettle();
            }
            controller.value = expanding;
            await tester.pump();
            final builds = playerBuilds;
            final layouts = playerLayouts;
            double playerInset() =>
                (tester
                            .widget<Padding>(
                              find.byKey(
                                const ValueKey('expanded-player-inset'),
                              ),
                            )
                            .padding
                        as EdgeInsets)
                    .left;
            expect(playerInset(), expanding ? 56 : 0);
            double alpha(bool expanded) => tester
                .widget<GlassDockLayer>(
                  find.byKey(
                    ValueKey(
                      expanded
                          ? 'expanded-dock-opacity'
                          : 'compact-dock-opacity',
                    ),
                  ),
                )
                .opacity;
            double scale(bool expanded) => tester
                .widget<Transform>(
                  find.byKey(
                    ValueKey(
                      expanded ? 'expanded-dock-scale' : 'compact-dock-scale',
                    ),
                  ),
                )
                .transform
                .storage[0];
            double phase(int ms, int duration, [int delay = 0]) => Curves
                .fastOutSlowIn
                .transform(((ms - delay) / duration).clamp(0.0, 1.0));
            expect(alpha(expanding), 0);
            expect(scale(expanding), closeTo(expanding ? .82 : .84, .0001));
            expect(alpha(!expanding), 1);
            await tester.pump(const Duration(milliseconds: 60));
            expect(playerInset(), inExclusiveRange(0, 56));
            expect(
              alpha(expanding),
              closeTo(
                phase(60, expanding ? 260 : 230, expanding ? 0 : 70),
                .0001,
              ),
            );
            expect(
              alpha(!expanding),
              closeTo(1 - phase(60, expanding ? 130 : 120), .0001),
            );
            expect(
              scale(expanding),
              closeTo(
                (expanding ? .82 : .84) +
                    (expanding ? .18 : .16) * phase(60, expanding ? 300 : 280),
                .0001,
              ),
            );
            expect(
              playerBuilds,
              builds,
              reason: 'animation ticks must not rebuild player content',
            );
            expect(
              tester
                  .widget<IgnorePointer>(
                    find
                        .ancestor(
                          of: find.byType(GlassNavigationBar),
                          matching: find.byType(IgnorePointer),
                        )
                        .first,
                  )
                  .ignoring,
              !expanding,
            );
            if (!expanding) {
              expect(
                find.byType(GlassNavigationBar).hitTestable(),
                findsNothing,
              );
            }
            expect(
              playerLayouts,
              layouts + 1,
              reason:
                  'only the player width relayouts to follow its glass inset',
            );
            final previous = [
              alpha(true),
              alpha(false),
              scale(true),
              scale(false),
            ];
            final size = tester.getSize(find.byType(ScrollNavigationDock));
            final insetBeforeReverse = playerInset();
            controller.value = !expanding;
            await tester.pump();
            expect([
              alpha(true),
              alpha(false),
              scale(true),
              scale(false),
            ], previous);
            expect(tester.getSize(find.byType(ScrollNavigationDock)), size);
            expect(playerInset(), insetBeforeReverse);
            controller.value = expanding;
            await tester.pumpAndSettle();
            expect(
              tester.getSize(find.byType(ScrollNavigationDock)).height,
              expanding ? 128 : 64,
            );
            expect(
              find.text('audio'),
              findsOneWidget,
              reason: 'outgoing player is retired',
            );
            if (!expanding) {
              final inset = find.byKey(
                const ValueKey('collapsed-navigation-inset'),
              );
              expect(tester.getSize(inset), const Size(52, 52));
              expect(
                find.ancestor(
                  of: inset,
                  matching: find.byType(GlassDockSurface),
                ),
                findsOneWidget,
              );
              final decoration =
                  tester.widget<DecoratedBox>(inset).decoration
                      as BoxDecoration;
              expect(decoration.color!.a, closeTo(.07, .0001));
              expect(
                decoration.border,
                Border.all(
                  color: Colors.white.withValues(alpha: .24),
                  width: .7,
                ),
              );
              expect(
                tester.getSize(
                  find.byKey(const ValueKey('collapsed-navigation')),
                ),
                const Size(60, 60),
              );
              await tester.tap(
                find.byKey(const ValueKey('collapsed-navigation')),
              );
              await tester.pumpAndSettle();
            }
            AppearanceSettings.instance.value = const AppearanceOptions(
              autoCollapseNavigation: false,
            );
            controller.value = false;
            await tester.pumpAndSettle();
            expect(
              find.byType(GlassNavigationBar).hitTestable(),
              findsOneWidget,
            );
            AppearanceSettings.instance.value = const AppearanceOptions();
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
  testWidgets(
    'outgoing controls lose focus and reduced motion interrupts immediately',
    (tester) async {
      final controller = ScrollNavigationController();
      final reduced = ValueNotifier(false);
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(reduced.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MiuixTheme(
          data: MiuixThemeData.light(),
          child: MaterialApp(
            home: ValueListenableBuilder<bool>(
              valueListenable: reduced,
              builder: (context, disabled, _) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(disableAnimations: disabled),
                child: Scaffold(
                  body: Align(
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      width: 360,
                      child: ScrollNavigationDock(
                        controller: controller,
                        hasPlayer: true,
                        icon: Icons.home_rounded,
                        label: 'Home',
                        player: const SizedBox(
                          height: 64,
                          child: Text('audio'),
                        ),
                        navigation: TextButton(
                          focusNode: focus,
                          onPressed: () {},
                          child: const Text('tabs'),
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
      focus.requestFocus();
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      controller.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(focus.hasFocus, isFalse);
      expect(focus.canRequestFocus, isFalse);
      reduced.value = true;
      await tester.pump();
      expect(find.text('tabs'), findsNothing);
      expect(tester.getSize(find.byType(ScrollNavigationDock)).height, 64);
      expect(tester.binding.transientCallbackCount, 0);
      controller.reveal();
      await tester.pump();
      expect(find.text('tabs').hitTestable(), findsOneWidget);
      expect(tester.getSize(find.byType(ScrollNavigationDock)).height, 128);
      expect(tester.takeException(), isNull);
    },
  );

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
        double density = 1,
      }) {
        controller.onNotification(
          ScrollUpdateNotification(
            metrics: FixedScrollMetrics(
              minScrollExtent: 0,
              maxScrollExtent: 1000,
              pixels: 200,
              viewportDimension: 400,
              axisDirection: axis,
              devicePixelRatio: density,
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
      for (var i = 0; i < 10; i++) {
        update(10);
      }
      expect(controller.value, isTrue);
      update(13);
      expect(controller.value, isFalse);
      update(-8);
      expect(controller.value, isFalse);
      update(-10);
      expect(controller.value, isFalse);
      update(-17);
      expect(controller.value, isTrue);
      update(40);
      controller.reveal();
      expect(controller.value, isTrue);
      update(5, density: 3);
      expect(controller.value, isFalse);
      update(-6, density: 3);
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
      final playerTop = tester.getTopLeft(find.text('player')).dy;
      final gesture = await tester.startGesture(const Offset(180, 480));
      await gesture.moveBy(const Offset(0, -90));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      if (!reduced) {
        expect(find.byType(GlassNavigationBar).hitTestable(), findsNothing);
        expect(
          tester.getSize(navigation).height,
          inExclusiveRange(64, expandedHeight),
        );
      } else {
        expect(find.byType(GlassNavigationBar), findsNothing);
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getSize(navigation).height, 64);
      final logo = find.byKey(const ValueKey('collapsed-navigation'));
      expect(logo.hitTestable(), findsOneWidget);
      expect(find.byType(GlassNavigationBar), findsNothing);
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
