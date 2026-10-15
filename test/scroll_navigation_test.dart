import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/ui/shell/scroll_navigation.dart';
import 'package:baka_music/ui/shell/workspace_page_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
    testWidgets(
      'scroll hides navigation and preserves player reduced=$reduced',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MiuixTheme(
            data: MiuixThemeData.light(),
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(disableAnimations: reduced),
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
        final navigation = find.byType(ScrollNavigationBar);
        final expandedHeight = tester.getSize(navigation).height;
        final playerTop = tester.getTopLeft(find.text('player')).dy;
        final gesture = await tester.startGesture(const Offset(180, 480));
        await gesture.moveBy(const Offset(0, -90));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        if (!reduced) {
          expect(tester.getSize(navigation).height, greaterThan(0));
          expect(tester.getSize(navigation).height, lessThan(expandedHeight));
        }
        await gesture.up();
        await tester.pumpAndSettle();
        expect(tester.getSize(navigation).height, 0);
        expect(
          tester.getTopLeft(find.text('player')).dy,
          greaterThan(playerTop),
        );
        expect(find.text('player').hitTestable(), findsOneWidget);
        await tester.drag(find.byType(ListView), const Offset(0, 60));
        await tester.pumpAndSettle();
        expect(tester.getSize(navigation).height, expandedHeight);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
