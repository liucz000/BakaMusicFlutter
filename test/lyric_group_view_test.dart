import 'package:baka_music/lyric/lyric_group_view.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'background layout retains rows, footprint, taps and entry motion: $brightness',
      (tester) async {
        var taps = 0;
        const group = NativeLyricGroup(0, [
          NativeLyricBackground(1, true),
          NativeLyricBackground(2, false),
        ]);
        Future<void> show(
          bool active, {
          int revision = 0,
          bool reduced = false,
        }) => tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 300,
                  child: LyricGroupView(
                    group: group,
                    heights: const [80, 40, 50],
                    active: active,
                    playing: true,
                    parameters: const NativeLyricSpringParameters(),
                    resumeRevision: revision,
                    motionEnabled: !reduced,
                    lineBuilder: (index) => GestureDetector(
                      onTap: () => taps++,
                      behavior: HitTestBehavior.opaque,
                      child: ColoredBox(
                        key: ValueKey('line-$index'),
                        color: Colors.blue,
                        child: Center(child: Text('row $index')),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await show(false);
        final main = tester.element(find.byKey(const ValueKey('line-0')));
        final background = tester.element(find.byKey(const ValueKey('line-1')));
        expect(tester.getSize(find.byType(LyricGroupView)).height, 80);
        await tester.tap(find.byKey(const ValueKey('line-0')));
        expect(taps, 1);
        await show(true);
        expect(tester.getSize(find.byType(LyricGroupView)).height, 170);
        expect(
          tester.element(find.byKey(const ValueKey('line-1'))),
          same(background),
        );
        expect(
          tester.element(find.byKey(const ValueKey('line-0'))),
          same(main),
        );
        await tester.pump(const Duration(milliseconds: 80));
        final translating = find.descendant(
          of: find.byType(LyricBackgroundMotion).first,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Transform && widget.transform.storage[13] != 0,
          ),
        );
        expect(translating, findsOneWidget);
        expect(
          tester.widget<Transform>(translating).transform.storage[13],
          inExclusiveRange(0, 32),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('line-0'))).dy,
          closeTo(40, .5),
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('line-2'))).dy,
          closeTo(120, .5),
        );
        await tester.tap(find.byKey(const ValueKey('line-2')));
        expect(taps, 2);
        await show(false);
        expect(tester.getSize(find.byType(LyricGroupView)).height, 80);
        expect(
          tester.element(find.byKey(const ValueKey('line-1'))),
          same(background),
        );
        await tester.pumpAndSettle();
        final ignoring = find.descendant(
          of: find.byType(LyricBackgroundMotion),
          matching: find.byType(IgnorePointer),
        );
        expect(
          tester
              .widgetList<IgnorePointer>(ignoring)
              .every((widget) => widget.ignoring),
          isTrue,
        );
        await show(true, revision: 1);
        await tester.pump();
        final fades = find.descendant(
          of: find.byType(LyricBackgroundMotion),
          matching: find.byType(FadeTransition),
        );
        expect(
          tester
              .widgetList<FadeTransition>(fades)
              .every((fade) => fade.opacity.value == 1),
          isTrue,
        );
        await show(false);
        await show(true, revision: 2, reduced: true);
        expect(tester.getSize(find.byType(LyricGroupView)).height, 170);
        final transforms = find.descendant(
          of: find.byType(LyricBackgroundMotion),
          matching: find.byType(Transform),
        );
        expect(
          tester
              .widgetList<Transform>(transforms)
              .every((widget) => widget.transform.storage[13] == 0),
          isTrue,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
